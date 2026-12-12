import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart' as wv;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'instagram.dart';
import 'translator.dart';
import 'settings.dart' show tr, Sfx;

typedef Downloaded = ({String path, String name});

String get _noNet => tr('لا يوجد اتصال بالإنترنت. تحقق من الشبكة ثم أعد المحاولة.', 'No internet connection. Check the network and try again.');
const _ua = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

/// يجلب قائمة جودات يوتيوب. العميل androidVr يعطي روابط مباشرة لا تحتاج حل تحدّي
/// جافاسكربت (غير متاح على أندرويد)، وبعض العملاء الأخرى تعطي روابط تُفتح لكن
/// لا ترسل أي بيانات (يظل التحميل 0%). لذلك نجرّبه أولًا ثم نرجع للافتراضي.
Future<StreamManifest> _ytManifest(YoutubeExplode yt, VideoId id) async {
  Object? last;
  for (final c in [YoutubeApiClient.androidVr, YoutubeApiClient.tv, YoutubeApiClient.ios, YoutubeApiClient.android]) {
    try {
      final m = await yt.videos.streamsClient.getManifest(id, ytClients: [c]).timeout(const Duration(seconds: 15));
      if (m.videoOnly.isNotEmpty || m.muxed.isNotEmpty) return m;
    } catch (e) {
      last = e;
    }
  }
  try {
    return await yt.videos.streamsClient.getManifest(id).timeout(const Duration(seconds: 20));
  } catch (e) {
    throw last ?? e;
  }
}

bool _isYoutube(Uri u) {
  final h = u.host.toLowerCase();
  return h == 'youtu.be' || h.endsWith('youtube.com') || h.endsWith('youtube-nocookie.com');
}

const _uaDesktop = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

String _shortErr(Object e) {
  final t = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 120 ? '${t.substring(0, 120)}…' : t;
}

bool _isIgHost(Uri u) {
  final h = u.host.toLowerCase();
  return h == 'instagr.am' || h.endsWith('instagram.com');
}

/// صفحات تيك توك (وليس سيرفرات الفيديو نفسها).
bool _isTikTok(Uri u) {
  final h = u.host.toLowerCase();
  return h == 'tiktok.com' || h == 'www.tiktok.com' || h == 'm.tiktok.com' || h == 'vm.tiktok.com' || h == 'vt.tiktok.com' || h == 'lite.tiktok.com';
}

/// صفحات فيسبوك (وليس سيرفرات الفيديو fbcdn).
bool _isFacebook(Uri u) {
  final h = u.host.toLowerCase();
  return h == 'fb.watch' || h == 'fb.com' || h.endsWith('.fb.com') || h == 'facebook.com' || h.endsWith('.facebook.com');
}

/// يحمّل الفيديو من رابط (يوتيوب أو رابط مباشر لملف فيديو) إلى مجلد الكاش.
/// يرجع null إذا أُلغي التحميل.
class LinkDownloader {
  // كوكيز مواقع تحتاجها سيرفرات الفيديو (تيك توك يرفض التحميل بدون كوكيز الصفحة)
  static final Map<String, String> _siteCookies = {};

  static void rememberCookies(String site, String cookie) {
    if (cookie.trim().isNotEmpty) _siteCookies[site] = cookie.trim();
  }

  /// يحدد الموقع من رابط الصفحة أو رابط الفيديو، ويحفظ الكوكيز المناسبة له.
  static void rememberCookiesForUrl(String url, String cookie) {
    final h = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (h.contains('tiktok')) rememberCookies('tiktok', cookie);
  }

  static String? _cookieFor(Uri u) {
    final h = u.host.toLowerCase();
    if (RegExp(r'(tiktok|byteoversea|ibyteimg|ibytedtos|bytedance|musical\.ly|ttwstatic)').hasMatch(h)) return _siteCookies['tiktok'];
    return null;
  }

  Future<Downloaded?> download(
    String raw, {
    required void Function(double? progress) onProgress,
    required bool Function() cancelled,
    String? referer,
    String? nameHint,
  }) async {
    var text = raw.trim();
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      throw TranslateException(tr('الرابط غير صحيح. الصق رابط الفيديو كاملًا.', 'The link is invalid. Paste the full video link.'));
    }
    final dir = await getTemporaryDirectory();
    try {
      // رابط صفحة تيك توك/فيسبوك (وليس ملفًا): نستخرج الفيديو منها أولًا
      if (referer == null && (_isTikTok(uri) || _isFacebook(uri) || _isIgHost(uri))) {
        final ex = await LinkExtractor().extract(text);
        if (ex.options.isEmpty) {
          throw TranslateException(tr('لم أجد فيديو في هذا الرابط.', 'No video found in this link.'));
        }
        return await download(
          ex.options.first.url,
          onProgress: onProgress,
          cancelled: cancelled,
          referer: ex.page,
          nameHint: nameHint ?? ex.title,
        );
      }
      if (_isYoutube(uri)) return await _youtube(text, dir, onProgress, cancelled);
      return await _direct(uri, dir, onProgress, cancelled, referer, nameHint);
    } on SocketException {
      throw TranslateException(_noNet);
    } on http.ClientException {
      throw TranslateException(_noNet);
    } on TimeoutException {
      throw TranslateException(tr('انتهت مهلة الاتصال بالرابط.', 'The connection to the link timed out.'));
    }
  }

  Future<Downloaded?> _direct(
    Uri uri,
    Directory dir,
    void Function(double?) onProgress,
    bool Function() cancelled,
    String? referer,
    String? nameHint,
  ) async {
    final id = uri.toString().hashCode.toUnsigned(32).toRadixString(16);
    final file = File('${dir.path}/link_$id.mp4');
    var name = 'video.mp4';
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    if (seg != null) {
      try {
        final d = Uri.decodeComponent(seg);
        if (d.contains('.')) name = d;
      } catch (_) {}
    }
    if (nameHint != null && nameHint.trim().isNotEmpty) {
      name = '${nameHint.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim()}.mp4';
    }
    if (await file.exists() && await file.length() > 0) return (path: file.path, name: name);

    final client = http.Client();
    final part = File('${file.path}.part');
    try {
      // روابط يوتيوب المباشرة (googlevideo) تُحمَّل على دفعات لتجنّب بطء/رفض الاتصال الطويل
      if (uri.host.toLowerCase().endsWith('googlevideo.com')) {
        final got = await _chunked(client, uri, part, onProgress, cancelled);
        if (got < 0) {
          if (await part.exists()) await part.delete();
          return null;
        }
        if (got < 1024) {
          if (await part.exists()) await part.delete();
          throw TranslateException(tr('الملف الذي تم تحميله فارغ أو غير صالح.', 'The downloaded file is empty or invalid.'));
        }
        await part.rename(file.path);
        return (path: file.path, name: name);
      }
      final req = http.Request('GET', uri)..headers['User-Agent'] = _ua;
      if (referer != null && referer.isNotEmpty) req.headers['Referer'] = referer;
      final ck = _cookieFor(uri);
      if (ck != null) {
        req.headers['Cookie'] = ck;
        req.headers.putIfAbsent('Referer', () => 'https://www.tiktok.com/');
      }
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw TranslateException(tr('تعذّر تحميل الرابط (رمز ${resp.statusCode}). تأكد أنه رابط مباشر لملف فيديو.', 'Could not download the link (code ${resp.statusCode}). Make sure it is a direct link to a video file.'));
      }
      final ct = (resp.headers['content-type'] ?? '').toLowerCase();
      if (ct.contains('text/html') || ct.contains('json')) {
        throw TranslateException(
            tr('هذا الرابط صفحة ويب وليس ملف فيديو مباشرًا. استخدم رابط يوتيوب أو رابطًا ينتهي بـ .mp4 مثلًا.', 'This link is a web page, not a direct video file. Use a YouTube link or a link ending in .mp4, for example.'));
      }
      if (ct.contains('mpegurl')) {
        throw TranslateException(tr('روابط البث المباشر (m3u8) غير مدعومة.', 'Live stream links (m3u8) are not supported.'));
      }
      final total = resp.contentLength;
      final sink = part.openWrite();
      var got = 0;
      var aborted = false;
      try {
        await for (final chunk in resp.stream) {
          if (cancelled()) {
            aborted = true;
            break;
          }
          sink.add(chunk);
          got += chunk.length;
          onProgress(total != null && total > 0 ? got / total : null);
        }
      } finally {
        await sink.close();
      }
      if (aborted) {
        if (await part.exists()) await part.delete();
        return null;
      }
      if (got < 1024) {
        if (await part.exists()) await part.delete();
        throw TranslateException(tr('الملف الذي تم تحميله فارغ أو غير صالح.', 'The downloaded file is empty or invalid.'));
      }
      await part.rename(file.path);
      return (path: file.path, name: name);
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  static const _ch = MethodChannel('audio_extractor');

  /// ينسخ الفيديو المحمَّل إلى مجلد Movies/VideoTranslator في المعرض ويرجع مكانه.
  static Future<String> saveToGallery(String path, String name) async {
    var n = _safeName(name);
    if (!n.contains('.')) n = '$n.mp4';
    try {
      final where = await _ch.invokeMethod<String>('save', {'path': path, 'name': n});
      return where ?? n;
    } on PlatformException catch (e) {
      throw TranslateException(tr('تعذّر حفظ الفيديو: ${e.message ?? e.code}', 'Could not save the video: ${e.message ?? e.code}'));
    }
  }

  /// يحمّل جودة يوتيوب محددة؛ إن كانت صورة فقط يحمّل الصوت ويدمجهما بالكود الأصلي للأندرويد.
  /// يجرّب عملاء يوتيوب واحدًا بعد الآخر، وإن فشلوا كلهم تظهر في الرسالة تفاصيل كل محاولة.
  Future<Downloaded?> downloadStreams(
    Quality q,
    String title, {
    required void Function(double? progress) onProgress,
    required bool Function() cancelled,
  }) async {
    final id = q.key.substring(0, q.key.lastIndexOf('_'));
    final want = q.video?.videoResolution.height ?? 360;
    return _ytAuto(id, title, want, onProgress, cancelled);
  }

  static final Map<String, ({DateTime t, String msg})> _ytFailed = {};

  /// العملاء بالترتيب: androidVr (لا يحتاج PO token) ثم ios ثم android ثم mweb.
  static List<(String, YoutubeApiClient)> get _ytClients => [
        ('androidVr', YoutubeApiClient.androidVr),
        ('tv', YoutubeApiClient.tv),
        ('ios', YoutubeApiClient.ios),
        ('android', YoutubeApiClient.android),
        ('mweb', YoutubeApiClient.mweb),
      ];

  static String _short(Object e) {
    var t = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    final r = t.indexOf('Reason:');
    if (r >= 0) t = 'unplayable - ${t.substring(r)}';
    return t.length > 160 ? '${t.substring(0, 160)}…' : t;
  }

  /// يقرأ الـ stream إلى ملف. أول بايتات لازم تصل خلال 12 ثانية وإلا نعتبر هذا الرابط لا يعمل.
  Future<bool> _pull(YoutubeExplode yt, StreamInfo info, File f, void Function(int n) onBytes, bool Function() cancelled) async {
    final sink = f.openWrite();
    final it = StreamIterator(yt.videos.streamsClient.get(info));
    var first = true;
    try {
      while (await it.moveNext().timeout(Duration(seconds: first ? 12 : 25))) {
        first = false;
        if (cancelled()) return false;
        final c = it.current;
        sink.add(c);
        onBytes(c.length);
      }
    } finally {
      try {
        await it.cancel().timeout(const Duration(seconds: 3), onTimeout: () => null);
      } catch (_) {}
      await sink.close();
    }
    return true;
  }

  Future<Downloaded?> _ytAuto(
    String videoId,
    String title,
    int wantHeight,
    void Function(double?) onProgress,
    bool Function() cancelled,
  ) async {
    final dir = await getTemporaryDirectory();
    final out = File('${dir.path}/yt_${videoId}_${wantHeight}p.mp4');
    final name = '${_safeName(title)} (${wantHeight}p).mp4';
    final outWebm = File('${dir.path}/yt_${videoId}_${wantHeight}p.webm');
    final nameWebm = '${_safeName(title)} (${wantHeight}p).webm';
    if (await out.exists() && await out.length() > 0) return (path: out.path, name: name);
    if (await outWebm.exists() && await outWebm.length() > 0) return (path: outWebm.path, name: nameWebm);

    // نفس الفيديو فشل قبل لحظات (مثلًا من الزر ثم من المحاولة الاحتياطية): لا نكرر الانتظار.
    final prev = _ytFailed[videoId];
    if (prev != null && DateTime.now().difference(prev.t).inSeconds < 15) {
      throw TranslateException(prev.msg);
    }

    final log = <String>[];
    final yt = YoutubeExplode();
    final tag = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final vf = File('${out.path}.$tag.v');
    final af = File('${out.path}.$tag.a');
    final part = File('${out.path}.$tag.part');
    Future<void> cleanup() async {
      for (final f in [vf, af, part]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }

    try {
      for (final (cname, client) in _ytClients) {
        if (cancelled()) return null;
        onProgress(null);
        StreamManifest m;
        try {
          m = await yt.videos.streamsClient
              .getManifest(VideoId(videoId), ytClients: [client]).timeout(const Duration(seconds: 15));
        } catch (e) {
          log.add('$cname: ${e is TimeoutException ? 'انتهت مهلة جلب البيانات' : _short(e)}');
          continue;
        }
        // الخطة (بالترتيب): 1) صورة H.264 داخل mp4 + صوت AAC  2) نسخة جاهزة (صوت وصورة معًا)
        // 3) صورة VP9 + صوت Opus داخل webm. الصيغ AV1/VP9 داخل mp4 لا يقبلها دامج أندرويد، فلا نختارها.
        bool isAvc(String c) {
          final t = c.toLowerCase();
          return t.startsWith('avc') || t.startsWith('h264');
        }

        bool isVp(String c) => c.toLowerCase().startsWith('vp');
        int near(int h) => (h - wantHeight).abs();
        final vids = m.videoOnly.where((v) => v.container.name == 'mp4' && isAvc(v.videoCodec)).toList()
          ..sort((a, b) {
            final d = near(a.videoResolution.height).compareTo(near(b.videoResolution.height));
            return d != 0 ? d : a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond);
          });
        final auds = m.audioOnly.where((a) => a.container.name == 'mp4').toList()
          ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
        final muxed = m.muxed.where((v) => v.container.name == 'mp4').toList()
          ..sort((a, b) => near(a.videoResolution.height).compareTo(near(b.videoResolution.height)));
        final wVids = m.videoOnly.where((v) => v.container.name == 'webm' && isVp(v.videoCodec)).toList()
          ..sort((a, b) {
            final d = near(a.videoResolution.height).compareTo(near(b.videoResolution.height));
            return d != 0 ? d : a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond);
          });
        final wAuds = m.audioOnly.where((a) => a.container.name == 'webm').toList()
          ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
        final plans = <(VideoStreamInfo, AudioStreamInfo?, bool)>[];
        if (vids.isNotEmpty && auds.isNotEmpty) plans.add((vids.first, auds.first, false));
        if (muxed.isNotEmpty) plans.add((muxed.first, null, false));
        if (wVids.isNotEmpty && wAuds.isNotEmpty) plans.add((wVids.first, wAuds.first, true));
        if (plans.isEmpty) {
          log.add('$cname: لا توجد جودات مناسبة للتحميل');
          continue;
        }
        for (final (v, a, isWebm) in plans) {
          if (cancelled()) return null;
          final total = v.size.totalBytes + (a?.size.totalBytes ?? 0);
          var done = 0;
          void bytes(int n) {
            done += n;
            onProgress(total > 0 ? (done / total * 0.97).clamp(0.0, 0.97) : null);
          }

          try {
            if (!await _pull(yt, v, vf, bytes, cancelled)) {
              await cleanup();
              return null;
            }
            if (a == null) {
              await vf.rename(out.path);
              return (path: out.path, name: name);
            }
            if (!await _pull(yt, a, af, bytes, cancelled)) {
              await cleanup();
              return null;
            }
            onProgress(0.98);
            await _ch.invokeMethod('mux', {'video': vf.path, 'audio': af.path, 'out': part.path, 'webm': isWebm});
            final target = isWebm ? outWebm : out;
            await part.rename(target.path);
            return (path: target.path, name: isWebm ? nameWebm : name);
          } on PlatformException catch (e) {
            // فشل الدمج لا يوقف المحاولة: نجرّب الخطة التالية (نسخة جاهزة أو webm) ثم العميل التالي.
            log.add('$cname (${v.videoResolution.height}p ${v.videoCodec}${isWebm ? ' webm' : ''}): ${tr('تعذّر دمج الصوت مع الفيديو', 'Could not merge audio with video')} - ${_short(e.message ?? e.code)}');
            await cleanup();
          } catch (e) {
            log.add('$cname (${v.videoResolution.height}p${a == null ? ' جاهز' : ''}): ${e is TimeoutException ? 'الرابط لا يرسل بيانات' : _short(e)}');
            await cleanup();
          }
        }
      }
    } finally {
      await cleanup();
      yt.close();
    }
    final msg = tr('تعذّر التحميل من يوتيوب بكل الطرق:\n${log.join('\n')}', 'Could not download from YouTube with any method:\n${log.join('\n')}');
    _ytFailed[videoId] = (t: DateTime.now(), msg: msg);
    throw TranslateException(msg);
  }

  /// يحمّل الملف على دفعات (Range). يرجع عدد البايتات، أو -1 عند الإلغاء.
  Future<int> _chunked(
    http.Client client,
    Uri uri,
    File part,
    void Function(double?) onProgress,
    bool Function() cancelled,
  ) async {
    const chunk = 9 * 1024 * 1024;
    var start = 0;
    int? total;
    final sink = part.openWrite();
    try {
      while (total == null || start < total) {
        if (cancelled()) return -1;
        final req = http.Request('GET', uri)
          ..headers['User-Agent'] = _ua
          ..headers['Range'] = 'bytes=$start-${start + chunk - 1}';
        final resp = await client.send(req).timeout(const Duration(seconds: 30));
        if (resp.statusCode == 416) break;
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          throw TranslateException(tr('تعذّر تحميل الرابط (رمز ${resp.statusCode}). قد يكون الرابط انتهت صلاحيته، استخرجه من جديد.', 'Could not download the link (code ${resp.statusCode}). The link may have expired, extract it again.'));
        }
        final cr = resp.headers['content-range'];
        if (cr != null && cr.contains('/')) {
          total ??= int.tryParse(cr.split('/').last);
        } else if (resp.statusCode == 200) {
          total ??= resp.contentLength;
        }
        var got = 0;
        await for (final c in resp.stream) {
          if (cancelled()) return -1;
          sink.add(c);
          got += c.length;
          start += c.length;
          onProgress(total != null && total > 0 ? start / total : null);
        }
        if (resp.statusCode == 200 || got == 0) break;
      }
    } finally {
      await sink.close();
    }
    return start;
  }

  Future<Downloaded?> _youtube(
    String url,
    Directory dir,
    void Function(double?) onProgress,
    bool Function() cancelled,
  ) async {
    onProgress(null);
    String id;
    var title = 'video';
    try {
      id = VideoId(url).value;
    } catch (_) {
      throw TranslateException(tr('رابط يوتيوب غير صحيح.', 'Invalid YouTube link.'));
    }
    final yt = YoutubeExplode();
    try {
      title = (await yt.videos.get(id).timeout(const Duration(seconds: 15))).title;
    } catch (_) {
      // نكمل بعنوان افتراضي
    } finally {
      yt.close();
    }
    // للترجمة والتحميل السريع نكتفي بـ 360p تقريبًا
    return _ytAuto(id, title, 360, onProgress, cancelled);
  }
}


typedef Quality = ({
  String label,
  String url,
  String info,
  String key,
  VideoStreamInfo? video,
  AudioStreamInfo? audio,
});

String _safeName(String s) {
  final t = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  return t.isEmpty ? 'video' : t;
}

/// يقرأ صفحة ويب (أو رابط يوتيوب) ويستخرج رابط الفيديو الرئيسي بكل جوداته المتاحة.
class _Cand {
  _Cand(this.url, this.tier, this.order, {this.q, this.explicit = false});
  final String url;
  int tier;
  final int order;
  int? q;
  bool explicit;
}

class LinkExtractor {
  // الأولوية (الأقل = الأفضل): 0 وسم og:video | 1 contentUrl | 2 وسم video/source أو كائن JSON فيه جودة |
  // 3 مشغّل يوتيوب مضمّن | 4 أي رابط ملف فيديو في الصفحة | +10 داخل iframe | +20 يبدو إعلانًا/معاينة.
  static final _metaRe = RegExp(
      r'''<meta[^>]+(?:property|name)=["'](?:og:video(?::secure_url|:url)?|twitter:player:stream)["'][^>]*>''',
      caseSensitive: false);
  static final _contentRe = RegExp(r'''content=["']([^"']+)["']''', caseSensitive: false);
  static final _tagRe = RegExp(r'<(?:video|source)\b[^>]*>', caseSensitive: false);
  static final _srcAttr = RegExp(r'''\b(?:src|data-src)=["']([^"']+)["']''', caseSensitive: false);
  static final _qAttr = RegExp(
      r'''\b(?:size|res|label|title|data-res|data-quality|data-label|quality|height)=["']([^"']+)["']''',
      caseSensitive: false);
  static final _objRe = RegExp(r'\{[^{}]{0,800}\}');
  static final _jqRe = RegExp(
      r'''["'](?:label|quality|res|resolution|height)["']?\s*:\s*["']?([0-9]{3,4}p?|[0-9]{3,5}x[0-9]{3,4}|[A-Za-z0-9 ]{2,6})''',
      caseSensitive: false);
  static final _ldRe = RegExp(r'''"contentUrl"\s*:\s*"([^"]+)"''', caseSensitive: false);
  static final _fileRe = RegExp(
      r'''https?://[^"'\s<>\\]+?\.(?:mp4|webm|mkv|mov|m4v)(?![A-Za-z0-9_])(?:\?[^"'\s<>\\]*)?''',
      caseSensitive: false);
  static final _m3u8Re = RegExp(r'''https?://[^"'\s<>\\]+?\.m3u8''', caseSensitive: false);
  static final _iframeRe = RegExp(r'''<iframe[^>]+?src=["']([^"']+)["']''', caseSensitive: false);
  static final _extRe = RegExp(r'\.(?:mp4|webm|mkv|mov|m4v)(?![A-Za-z0-9_])', caseSensitive: false);
  static final _junkRe = RegExp(
      r'(preview|trailer|sprite|thumb|teaser|banner|promo|advert|/ads?/|[_\-.]ads?[_\-./]|intro|sample)',
      caseSensitive: false);
  static final _titleMetaRe =
      RegExp(r'''<meta[^>]+property=["']og:title["'][^>]*>''', caseSensitive: false);
  static final _titleTagRe = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false);

  static int? _okQ(int h) => (h >= 144 && h <= 4320) ? h : null;

  static int? _qualityOf(String s) {
    final t = s.toLowerCase().trim();
    var m = RegExp(r'(\d{3,4})\s*p(?![a-z])').firstMatch(t);
    if (m != null) return _okQ(int.parse(m.group(1)!));
    m = RegExp(r'\d{3,5}\s*x\s*(\d{3,4})').firstMatch(t);
    if (m != null) return _okQ(int.parse(m.group(1)!));
    if (RegExp(r'^\d{3,4}$').hasMatch(t)) {
      final n = int.parse(t);
      return const [144, 240, 360, 480, 540, 576, 720, 1080, 1440, 2160, 4320].contains(n) ? n : null;
    }
    if (t == '4k' || t == 'uhd') return 2160;
    if (t == 'fhd' || t == 'full hd') return 1080;
    if (t == 'hd') return 720;
    if (t == 'sd') return 480;
    return null;
  }

  static int? _urlQ(String url) {
    final a = _qualityOf(url);
    if (a != null) return a;
    final m = RegExp(r'[_\-/](144|240|360|480|720|1080|1440|2160)(?=[_\-./?])').firstMatch(url);
    return m == null ? null : int.parse(m.group(1)!);
  }

  static String _norm(String url) => url
      .toLowerCase()
      .replaceAll(RegExp(r'\d{3,4}p(?![a-z])'), 'Q')
      .replaceAll(RegExp(r'\d{3,5}x\d{3,4}'), 'Q')
      .replaceAll(RegExp(r'[_\-/](144|240|360|480|720|1080|1440|2160)(?=[_\-./?])'), '/Q');

  Future<String> _get(Uri u, {String? referer, String? ua}) async {
    final r = await http.get(u, headers: {
      'User-Agent': ua ?? _ua,
      'Accept-Language': 'en-US,en;q=0.8,ar;q=0.6',
      if (referer != null) 'Referer': referer,
    }).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw TranslateException(tr('تعذّر فتح الصفحة (رمز ${r.statusCode}).', 'Could not open the page (code ${r.statusCode}).'));
    }
    return utf8
        .decode(r.bodyBytes, allowMalformed: true)
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u0025', '%')
        .replaceAll('&amp;', '&');
  }

  String? _youtubeEmbed(Uri u) {
    if (!_isYoutube(u)) return null;
    final segs = u.pathSegments;
    final i = segs.indexOf('embed');
    if (i >= 0 && i + 1 < segs.length) return 'https://youtu.be/${segs[i + 1]}';
    if (u.host == 'youtu.be' || u.path == '/watch') return u.toString();
    return null;
  }

  /// حجم الملف من الترويسات فقط (بدون تحميله) لاختيار الأكبر عند التعادل.
  Future<int> _size(String url, String referer) async {
    final c = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = _ua
        ..headers['Referer'] = referer
        ..headers['Range'] = 'bytes=0-0';
      final r = await c.send(req).timeout(const Duration(seconds: 8));
      final cr = r.headers['content-range'];
      if (cr != null && cr.contains('/')) return int.tryParse(cr.split('/').last) ?? 0;
      return r.contentLength ?? 0;
    } catch (_) {
      return 0;
    } finally {
      c.close();
    }
  }

  String? _titleOf(String html) {
    String? t;
    final m = _titleMetaRe.firstMatch(html);
    if (m != null) t = _contentRe.firstMatch(m.group(0)!)?.group(1);
    t ??= _titleTagRe.firstMatch(html)?.group(1);
    t = t?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t == null || t.isEmpty) return null;
    return t.length > 80 ? t.substring(0, 80) : t;
  }

  void _scan(String html, Uri base, Map<String, _Cand> out, Set<String> hls, List<Uri> frames, int bump) {
    var n = out.length;
    void add(String? raw, int tier, {bool anyExt = false, int? q, bool explicit = false}) {
      if (raw == null) return;
      final v = raw.trim();
      if (v.isEmpty || v.startsWith('data:') || v.startsWith('blob:')) return;
      final u = base.resolve(v);
      if (u.scheme != 'http' && u.scheme != 'https') return;
      String url;
      final yt = _youtubeEmbed(u);
      if (yt != null) {
        url = yt;
      } else {
        final low = u.toString().toLowerCase();
        if (low.contains('.m3u8')) {
          hls.add(u.toString());
          return;
        }
        if (!anyExt && !_extRe.hasMatch(low)) return;
        url = u.toString();
      }
      var t = tier + bump;
      if (_junkRe.hasMatch(url)) t += 20;
      final ex = out[url];
      if (ex == null) {
        out[url] = _Cand(url, t, n++, q: q ?? _urlQ(url), explicit: explicit);
      } else {
        if (t < ex.tier) ex.tier = t;
        if (q != null) {
          ex.q = q;
          ex.explicit = ex.explicit || explicit;
        }
      }
    }

    for (final m in _metaRe.allMatches(html)) {
      add(_contentRe.firstMatch(m.group(0)!)?.group(1), 0);
    }
    for (final m in _ldRe.allMatches(html)) {
      add(m.group(1), 1, anyExt: true);
    }
    for (final m in _tagRe.allMatches(html)) {
      final tag = m.group(0)!;
      final ql = _qAttr.firstMatch(tag)?.group(1);
      final q = ql == null ? null : _qualityOf(ql);
      add(_srcAttr.firstMatch(tag)?.group(1), 2, anyExt: true, q: q, explicit: q != null);
    }
    for (final m in _objRe.allMatches(html)) {
      final o = m.group(0)!;
      final f = _fileRe.firstMatch(o);
      final qm = _jqRe.firstMatch(o);
      if (f == null || qm == null) continue;
      final q = _qualityOf(qm.group(1)!);
      if (q != null) add(f.group(0), 2, q: q, explicit: true);
    }
    for (final m in _iframeRe.allMatches(html)) {
      final v = m.group(1)!.trim();
      if (v.isEmpty || v.startsWith('about:') || v.startsWith('javascript:')) continue;
      final u = base.resolve(v);
      if (u.scheme != 'http' && u.scheme != 'https') continue;
      if (_youtubeEmbed(u) != null) {
        add(v, 3);
      } else {
        frames.add(u);
      }
    }
    for (final m in _fileRe.allMatches(html)) {
      add(m.group(0), 4);
    }
    for (final m in _m3u8Re.allMatches(html)) {
      hls.add(m.group(0)!);
    }
  }

  Future<({String page, String? title, List<Quality> options})> _youtube(String text) async {
    final yt = YoutubeExplode();
    try {
      final video = await yt.videos.get(text);
      final manifest = await _ytManifest(yt, video.id);
      String mb(num b) => (b / 1048576).toStringAsFixed(1);

      final muxed = manifest.muxed.toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      final vOnly = manifest.videoOnly.toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      AudioStreamInfo? bestAudio(String container) {
        final l = manifest.audioOnly.where((a) => a.container.name == container).toList()
          ..sort((a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond));
        return l.isEmpty ? null : l.last;
      }

      final audioMp4 = bestAudio('mp4');
      final audioWebm = bestAudio('webm');
      final byH = <int, Quality>{};

      // 1) صوت وصورة جاهزان معًا (تحميل مباشر)
      for (final s in muxed) {
        final h = s.videoResolution.height;
        byH.putIfAbsent(
            h,
            () => (
                  label: '${h}p',
                  url: s.url.toString(),
                  info: tr('صوت وصورة معًا • ${mb(s.size.totalBytes)} MB • ${s.container.name}', 'Video and audio together • ${mb(s.size.totalBytes)} MB • ${s.container.name}'),
                  key: '${video.id.value}_${h}p',
                  video: s,
                  audio: null,
                ));
      }
      // 2) جودات أعلى: صورة وصوت منفصلان يُدمجان تلقائيًا (mp4 أولًا ثم webm)
      for (final pass in const ['mp4', 'webm']) {
        final a = pass == 'mp4' ? audioMp4 : audioWebm;
        if (a == null) continue;
        for (final v in vOnly) {
          if (v.container.name != pass) continue;
          // نعرض فقط الجودات التي يستطيع الجهاز دمجها: H.264 داخل mp4، و VP9/VP8 داخل webm.
          final vc = v.videoCodec.toLowerCase();
          if (pass == 'mp4' ? !(vc.startsWith('avc') || vc.startsWith('h264')) : !vc.startsWith('vp')) continue;
          final h = v.videoResolution.height;
          if (byH.containsKey(h)) continue;
          final fps = v.framerate.framesPerSecond.round();
          byH[h] = (
            label: fps > 30 ? '${h}p$fps' : '${h}p',
            url: v.url.toString(),
            info: tr('صورة وصوت منفصلان يُدمجان تلقائيًا • ${mb(v.size.totalBytes + a.size.totalBytes)} MB • $pass', 'Separate video and audio, merged automatically • ${mb(v.size.totalBytes + a.size.totalBytes)} MB • $pass'),
            key: '${video.id.value}_${h}p',
            video: v,
            audio: a,
          );
        }
      }
      if (byH.isEmpty) throw TranslateException(tr('لا توجد نسخة قابلة للتحميل لهذا الفيديو.', 'There is no downloadable version of this video.'));
      final hs = byH.keys.toList()..sort((a, b) => b.compareTo(a));
      return (page: text, title: video.title, options: [for (final h in hs) byH[h]!]);
    } on YoutubeExplodeException catch (e) {
      throw TranslateException(tr('تعذّر جلب الفيديو من يوتيوب: ${e.message}', 'Could not fetch the video from YouTube: ${e.message}'));
    } on SocketException {
      throw TranslateException(_noNet);
    } on http.ClientException {
      throw TranslateException(_noNet);
    } finally {
      yt.close();
    }
  }

  static const _b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  bool _isInstagram(Uri u) {
    final h = u.host.toLowerCase();
    return h == 'instagr.am' || h.endsWith('instagram.com');
  }

  String? _igMediaId(Uri u) {
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.length >= 3 && segs[0] == 'stories' && RegExp(r'^\d+$').hasMatch(segs[2])) return segs[2];
    for (var i = 0; i < segs.length - 1; i++) {
      if (const ['p', 'reel', 'reels', 'tv'].contains(segs[i])) {
        var code = segs[i + 1];
        if (code.length > 28) code = code.substring(0, code.length - 28);
        var id = BigInt.zero;
        for (final ch in code.split('')) {
          final k = _b64.indexOf(ch);
          if (k < 0) return null;
          id = id * BigInt.from(64) + BigInt.from(k);
        }
        return id.toString();
      }
    }
    return null;
  }


  String? _igCode(Uri u) {
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segs.length - 1; i++) {
      if (const ['p', 'reel', 'reels', 'tv'].contains(segs[i])) return segs[i + 1];
    }
    return null;
  }


  /// أقوى طريقة لإنستجرام: صفحة ويب مخفية بنفس جلسة تسجيل الدخول تجلب بيانات المنشور من نفس نطاق إنستجرام
  /// (مثل المتصفح تمامًا)، فلا يميّز إنستجرام بينها وبين طلب عادي.
  Future<String?> _igViaWebView(String code) async {
    final done = Completer<String?>();
    wv.WebViewController? ctrl;
    try {
      final js = r"""
(function () {
  function done(u) { try { IGF.postMessage(u || ''); } catch (e) {} }
  function pick(j) {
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
  try {
    var code = '__CODE__';
    if (code.length > 28) code = code.substring(0, code.length - 28);
    var a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    var id = BigInt(0), b = BigInt(64);
    for (var i = 0; i < code.length; i++) {
      var k = a.indexOf(code.charAt(i));
      if (k < 0) { done(''); return; }
      id = id * b + BigInt(k);
    }
    var csrf = (document.cookie.match(/csrftoken=([^;]+)/) || [])[1] || '';
    var h = { 'X-IG-App-ID': '936619743392459', 'X-ASBD-ID': '129477', 'X-Requested-With': 'XMLHttpRequest', 'X-CSRFToken': csrf };
    fetch('/api/v1/media/' + id.toString() + '/info/', { credentials: 'include', headers: h })
      .then(function (r) { return r.json(); })
      .then(function (j) { done(pick(j)); })
      .catch(function () { done(''); });
  } catch (e) { done(''); }
})();
""".replaceAll('__CODE__', code);
      var started = false;
      final c = wv.WebViewController();
      ctrl = c;
      await c.setJavaScriptMode(wv.JavaScriptMode.unrestricted);
      await c.setUserAgent(_ua);
      await c.addJavaScriptChannel('IGF', onMessageReceived: (m) {
        if (!done.isCompleted) done.complete(m.message.isEmpty ? null : m.message);
      });
      await c.setNavigationDelegate(wv.NavigationDelegate(
        onPageFinished: (u) {
          if (started) return;
          started = true;
          c.runJavaScript(js).catchError((_) {
            if (!done.isCompleted) done.complete(null);
          });
        },
        onWebResourceError: (e) {
          if (!started && !done.isCompleted) done.complete(null);
        },
      ));
      await c.loadRequest(Uri.parse('https://www.instagram.com/robots.txt'));
      return await done.future.timeout(const Duration(seconds: 25), onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      try {
        await ctrl?.loadRequest(Uri.parse('about:blank'));
      } catch (_) {}
    }
  }

  /// بديل عندما يرد API إنستجرام بلا بيانات: نقرأ صفحة التضمين ثم صفحة المنشور ونبحث فيها عن رابط الفيديو.
  Future<({String page, String? title, List<Quality> options})?> _igFallback(Uri uri, String cookies) async {
    final code = _igCode(uri);
    final loggedIn = cookies.contains('sessionid=');
    ({String page, String? title, List<Quality> options})? viaWeb(String? u) => (u == null || !u.startsWith('http'))
        ? null
        : (page: uri.toString(), title: 'instagram', options: [(label: tr('الجودة الأصلية', 'Original quality'), url: u, info: 'Instagram', key: '', video: null, audio: null)]);
    if (loggedIn && code != null) {
      final r = viaWeb(await _igViaWebView(code));
      if (r != null) return r;
    }
    final pages = <(String, Map<String, String>)>[
      if (code != null) ('https://www.instagram.com/p/$code/embed/captioned/', {'User-Agent': _ua, 'Accept-Language': 'en-US,en;q=0.9'}),
      (uri.toString(), {'User-Agent': _ua, 'Accept-Language': 'en-US,en;q=0.9', if (loggedIn) 'Cookie': cookies}),
      if (code != null) ('https://www.instagram.com/reel/$code/', {'User-Agent': _ua, 'Accept-Language': 'en-US,en;q=0.9', if (loggedIn) 'Cookie': cookies}),
    ];
    final res = <RegExp>[
      RegExp(r'"video_url":"(https:[^"]+)"'),
      RegExp(r'"video_versions":\[\{[^\]]*?"url":"(https:[^"]+)"'),
      RegExp(r'"playable_url(?:_quality_hd)?":"(https:[^"]+)"'),
      RegExp(r'<meta[^>]+property="og:video(?::secure_url)?"[^>]+content="([^"]+)"'),
      RegExp(r'(https:[^"\s<>\\]+?\.mp4[^"\s<>\\]*)'),
    ];
    for (final (url, headers) in pages) {
      try {
        final r = await http.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) continue;
        final html = utf8
            .decode(r.bodyBytes, allowMalformed: true)
            .replaceAll(r'\"', '"')
            .replaceAll(r'\/', '/')
            .replaceAll(r'\u0026', '&')
            .replaceAll(r'\u0025', '%')
            .replaceAll('&amp;', '&');
        for (final re in res) {
          final m = re.firstMatch(html);
          if (m == null) continue;
          final v = m.group(1)!;
          if (!v.startsWith('http') || v.contains('.jpg')) continue;
          return (
            page: uri.toString(),
            title: 'instagram',
            options: [(label: tr('الجودة الأصلية', 'Original quality'), url: v, info: 'Instagram', key: '', video: null, audio: null)],
          );
        }
      } catch (_) {}
    }
    return null;
  }

  Future<({String page, String? title, List<Quality> options})> _instagram(Uri uri) async {
    final id = _igMediaId(uri);
    if (id == null) {
      throw TranslateException(tr('رابط إنستجرام غير مدعوم. استخدم رابط منشور أو ريلز أو ستوري.', 'This Instagram link is not supported. Use a post, reel or story link.'));
    }
    final cookies = await InstagramAuth.cookies();
    final loggedIn = cookies.contains('sessionid=');
    final csrf = InstagramAuth.cookie(cookies, 'csrftoken');
    final headers = {
      'User-Agent': _ua,
      'X-IG-App-ID': '936619743392459',
      'X-ASBD-ID': '129477',
      'X-Requested-With': 'XMLHttpRequest',
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
      'Referer': 'https://www.instagram.com/',
      if (loggedIn) 'Cookie': cookies,
      if (csrf != null) 'X-CSRFToken': csrf,
    };

    Map<String, dynamic>? data;
    var needLogin = false, notFound = false;
    try {
      for (final host in const ['https://www.instagram.com', 'https://i.instagram.com']) {
        final r = await http
            .get(Uri.parse('$host/api/v1/media/$id/info/'), headers: headers)
            .timeout(const Duration(seconds: 20));
        final body = utf8.decode(r.bodyBytes, allowMalformed: true);
        if (r.statusCode == 200) {
          try {
            data = jsonDecode(body) as Map<String, dynamic>;
            break;
          } catch (_) {}
        } else if (r.statusCode == 404) {
          notFound = true;
        } else if (r.statusCode == 401 ||
            r.statusCode == 403 ||
            body.contains('login_required') ||
            body.contains('checkpoint_required')) {
          needLogin = true;
        }
      }
    } on SocketException {
      throw TranslateException(_noNet);
    } on http.ClientException {
      throw TranslateException(_noNet);
    } on TimeoutException {
      throw TranslateException(tr('انتهت مهلة الاتصال بإنستجرام.', 'The connection to Instagram timed out.'));
    }

    if (data == null) {
      final fb = await _igFallback(uri, cookies);
      if (fb != null) return fb;
      if (!loggedIn) throw LoginRequiredException();
      if (needLogin) {
        throw LoginRequiredException(tr('انتهت جلسة إنستجرام أو الحساب لا يملك صلاحية لهذا المنشور. سجّل الدخول من جديد.', 'The Instagram session expired or the account has no access to this post. Log in again.'));
      }
      if (notFound) throw TranslateException(tr('المنشور غير موجود، أو هو خاص ولا يتابعه حسابك.', 'The post does not exist, or it is private and your account does not follow it.'));
      throw TranslateException(tr('تعذّر جلب بيانات المنشور من إنستجرام.', 'Could not fetch the post data from Instagram.'));
    }

    final items = data['items'];
    if (items is! List || items.isEmpty || items.first is! Map) {
      // إنستجرام أحيانًا يرد 200 بقائمة فارغة: نجرّب صفحة التضمين وصفحة المنشور نفسها.
      final fb = await _igFallback(uri, cookies);
      if (fb != null) return fb;
      if (!loggedIn) throw LoginRequiredException();
      throw TranslateException(tr('لم أجد بيانات لهذا المنشور. جرّب تسجيل الدخول من جديد في إنستجرام، أو قد يكون المنشور خاصًا.', 'No data found for this post. Try logging in to Instagram again, or the post may be private.'));
    }
    final item = items.first as Map;
    var versions = item['video_versions'];
    if (versions is! List && item['carousel_media'] is List) {
      for (final c in item['carousel_media'] as List) {
        if (c is Map && c['video_versions'] is List) {
          versions = c['video_versions'];
          break;
        }
      }
    }
    if (versions is! List || versions.isEmpty) {
      throw TranslateException(tr('هذا المنشور لا يحتوي على فيديو (صورة فقط).', 'This post has no video (image only).'));
    }
    final byH = <int, Quality>{};
    for (final v in versions) {
      if (v is! Map || v['url'] == null) continue;
      final h = (v['height'] as num?)?.toInt() ?? 0;
      final w = (v['width'] as num?)?.toInt() ?? 0;
      byH.putIfAbsent(
          h,
          () => (
                label: h > 0 ? '${h}p' : tr('الجودة الأصلية', 'Original quality'),
                url: v['url'].toString(),
                info: tr('إنستجرام • ${w}x$h', 'Instagram • ${w}x$h'),
                key: '',
                video: null,
                audio: null,
              ));
    }
    if (byH.isEmpty) throw TranslateException(tr('لم أجد رابط فيديو في هذا المنشور.', 'No video link found in this post.'));
    final hs = byH.keys.toList()..sort((a, b) => b.compareTo(a));

    String? title;
    final cap = item['caption'];
    if (cap is Map && cap['text'] != null) title = cap['text'].toString();
    title ??= (item['user'] is Map ? (item['user'] as Map)['username']?.toString() : null);
    title = title?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title != null && title.length > 60) title = title.substring(0, 60);
    if (title != null && title.isEmpty) title = null;
    return (page: uri.toString(), title: title ?? 'instagram', options: [for (final h in hs) byH[h]!]);
  }


  // ───────────────────────── تيك توك ─────────────────────────

  static final _ttJson = RegExp(r'<script[^>]+id="__UNIVERSAL_DATA_FOR_REHYDRATION__"[^>]*>(.*?)</script>', dotAll: true);
  static final _ttSigi = RegExp(r'<script[^>]+id="SIGI_STATE"[^>]*>(.*?)</script>', dotAll: true);

  /// يتتبّع التحويلات يدويًا (روابط vm.tiktok.com و fb.watch و /share/ تحوّل لصفحة الفيديو الحقيقية).
  Future<Uri> _resolveRedirects(Uri u) async {
    var cur = u;
    final c = http.Client();
    try {
      for (var i = 0; i < 6; i++) {
        final req = http.Request('GET', cur)
          ..followRedirects = false
          ..headers['User-Agent'] = _uaDesktop
          ..headers['Accept-Language'] = 'en-US,en;q=0.9';
        final r = await c.send(req).timeout(const Duration(seconds: 15));
        final loc = r.headers['location'];
        try {
          await r.stream.drain<void>();
        } catch (_) {}
        if (r.statusCode >= 300 && r.statusCode < 400 && loc != null && loc.isNotEmpty) {
          cur = cur.resolve(loc);
          continue;
        }
        break;
      }
    } catch (_) {
      // نكتفي بآخر رابط وصلنا له
    } finally {
      c.close();
    }
    return cur;
  }

  String _cookieString(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final out = <String>[];
    for (final p in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_\-\.]+=)'))) {
      final nv = p.split(';').first.trim();
      if (nv.contains('=')) out.add(nv);
    }
    return out.join('; ');
  }

  ({String page, String? title, List<Quality> options})? _parseTiktok(String html, String page) {
    Map? item;
    final m = _ttJson.firstMatch(html);
    if (m != null) {
      try {
        final j = jsonDecode(m.group(1)!) as Map;
        final det = (j['__DEFAULT_SCOPE__'] as Map?)?['webapp.video-detail'] as Map?;
        item = (det?['itemInfo'] as Map?)?['itemStruct'] as Map?;
      } catch (_) {}
    }
    if (item == null) {
      final s2 = _ttSigi.firstMatch(html);
      if (s2 != null) {
        try {
          final j = jsonDecode(s2.group(1)!) as Map;
          final mod = j['ItemModule'];
          if (mod is Map && mod.isNotEmpty) item = mod.values.first as Map?;
        } catch (_) {}
      }
    }
    final video = item?['video'];
    if (item == null || video is! Map) return null;

    final opts = <String, String>{};
    final infos = video['bitrateInfo'];
    if (infos is List) {
      final list = infos.whereType<Map>().toList()
        ..sort((a, b) => ((b['Bitrate'] as num?) ?? 0).compareTo((a['Bitrate'] as num?) ?? 0));
      for (final b in list) {
        final pa = b['PlayAddr'];
        if (pa is! Map) continue;
        final urls = pa['UrlList'];
        if (urls is! List || urls.isEmpty) continue;
        final w = (pa['Width'] as num?)?.toInt() ?? 0;
        final h = (pa['Height'] as num?)?.toInt() ?? 0;
        var side = (w > 0 && h > 0) ? (w < h ? w : h) : h;
        if (side == 0) side = int.tryParse(RegExp(r'_(\d{3,4})_').firstMatch('${b['GearName']}')?.group(1) ?? '') ?? 0;
        opts.putIfAbsent(side > 0 ? '${side}p' : 'HD', () => '${urls.first}');
      }
    }
    if (opts.isEmpty) {
      final play = '${video['playAddr'] ?? ''}';
      final dl = '${video['downloadAddr'] ?? ''}';
      if (play.startsWith('http')) {
        opts[tr('الأصلية', 'Original')] = play;
      } else if (dl.startsWith('http')) {
        opts[tr('الأصلية', 'Original')] = dl;
      }
    }
    if (opts.isEmpty) return null;
    var title = '${item['desc'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    final who = '${(item['author'] is Map ? (item['author'] as Map)['uniqueId'] : '') ?? ''}';
    if (title.isEmpty) title = 'TikTok';
    if (who.isNotEmpty) title = '$who - $title';
    if (title.length > 80) title = title.substring(0, 80);
    return (
      page: page,
      title: title,
      options: [for (final e in opts.entries) (label: e.key, url: e.value, info: 'TikTok', key: '', video: null, audio: null)],
    );
  }

  /// خدمة خارجية (tikwm.com) كاحتياط لو صفحة تيك توك رفضت الطلب (كابتشا أو حظر).
  Future<({String page, String? title, List<Quality> options})?> _tiktokApi(Uri uri) async {
    final r = await http
        .get(Uri.parse('https://www.tikwm.com/api/?hd=1&url=${Uri.encodeComponent(uri.toString())}'), headers: {'User-Agent': _uaDesktop})
        .timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
    if (j is! Map || j['code'] != 0 || j['data'] is! Map) return null;
    final d = j['data'] as Map;
    String abs(Object? u) {
      final t = '${u ?? ''}';
      if (t.isEmpty) return '';
      return t.startsWith('http') ? t : 'https://www.tikwm.com$t';
    }

    final hd = abs(d['hdplay']);
    final sd = abs(d['play']);
    if (hd.isEmpty && sd.isEmpty) return null;
    var title = '${d['title'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title.isEmpty) title = 'TikTok';
    if (title.length > 80) title = title.substring(0, 80);
    return (
      page: uri.toString(),
      title: title,
      options: [
        if (hd.isNotEmpty) (label: 'HD', url: hd, info: 'TikTok', key: '', video: null, audio: null),
        if (sd.isNotEmpty && sd != hd) (label: 'SD', url: sd, info: 'TikTok', key: '', video: null, audio: null),
      ],
    );
  }

  Future<({String page, String? title, List<Quality> options})> _tiktok(Uri uri) async {
    final errs = <String>[];
    try {
      final page = await _resolveRedirects(uri);
      final r = await http.get(page, headers: {
        'User-Agent': _uaDesktop,
        'Accept-Language': 'en-US,en;q=0.9',
        'Referer': 'https://www.tiktok.com/',
      }).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        final res = _parseTiktok(utf8.decode(r.bodyBytes, allowMalformed: true), page.toString());
        if (res != null) {
          LinkDownloader.rememberCookies('tiktok', _cookieString(r.headers['set-cookie']));
          return res;
        }
        errs.add('page: no data');
      } else {
        errs.add('page: ${r.statusCode}');
      }
    } on SocketException {
      throw TranslateException(_noNet);
    } on http.ClientException {
      throw TranslateException(_noNet);
    } catch (e) {
      errs.add('page: ${_shortErr(e)}');
    }
    try {
      final api = await _tiktokApi(uri);
      if (api != null) return api;
      errs.add('api: no data');
    } catch (e) {
      errs.add('api: ${_shortErr(e)}');
    }
    throw TranslateException(tr(
        'تعذّر استخراج فيديو تيك توك (قد يكون خاصًا أو محذوفًا أو تيك توك رفض الطلب).\n${errs.join('\n')}',
        'Could not extract the TikTok video (it may be private, deleted, or TikTok refused the request).\n${errs.join('\n')}'));
  }

  // ───────────────────────── فيسبوك ─────────────────────────

  static final _fbHd = RegExp(r'"(?:browser_native_hd_url|playable_url_quality_hd|hd_src_no_ratelimit|hd_src)":"(https:[^"]+)"');
  static final _fbSd = RegExp(r'"(?:browser_native_sd_url|playable_url|sd_src_no_ratelimit|sd_src)":"(https:[^"]+)"');
  static final _fbProg = RegExp(r'"progressive_url":"(https:[^"]+)"[\s\S]{0,260}?"quality":"(HD|SD)"');

  Future<({String page, String? title, List<Quality> options})?> _facebook(Uri uri) async {
    var page = uri;
    try {
      if (uri.host.toLowerCase() == 'fb.watch' || uri.path.contains('/share/')) page = await _resolveRedirects(uri);
    } catch (_) {}
    final targets = <Uri>[page];
    if (page.host.toLowerCase() != 'm.facebook.com' && page.host.toLowerCase().endsWith('facebook.com')) {
      targets.add(page.replace(host: 'm.facebook.com'));
    }
    for (final t in targets) {
      try {
        final html = await _get(t, ua: _uaDesktop);
        String? hd = _fbHd.firstMatch(html)?.group(1);
        String? sd = _fbSd.firstMatch(html)?.group(1);
        for (final m in _fbProg.allMatches(html)) {
          if (m.group(2) == 'HD') hd ??= m.group(1);
          if (m.group(2) == 'SD') sd ??= m.group(1);
        }
        if (hd == null && sd == null) continue;
        var title = _titleOf(html) ?? 'Facebook';
        title = title.replaceAll(RegExp(r'\s*\|\s*Facebook\s*$'), '').trim();
        if (title.isEmpty) title = 'Facebook';
        return (
          page: page.toString(),
          title: title,
          options: [
            if (hd != null) (label: 'HD', url: hd, info: 'Facebook', key: '', video: null, audio: null),
            if (sd != null && sd != hd) (label: 'SD', url: sd, info: 'Facebook', key: '', video: null, audio: null),
          ],
        );
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Future<({String page, String? title, List<Quality> options})> extract(String raw) async {
    var text = raw.trim();
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      throw TranslateException(tr('الرابط غير صحيح. الصق رابط الصفحة كاملًا.', 'The link is invalid. Paste the full page link.'));
    }
    if (_isYoutube(uri)) return _youtube(text);
    if (_isInstagram(uri)) return _instagram(uri);
    if (_isTikTok(uri)) return _tiktok(uri);
    if (_isFacebook(uri)) {
      final fb = await _facebook(uri);
      if (fb != null) return fb;
    }

    final found = <String, _Cand>{};
    final hls = <String>{};
    final frames = <Uri>[];
    String? title;
    try {
      final html = await _get(uri);
      title = _titleOf(html);
      _scan(html, uri, found, hls, frames, 0);
      // لا نفحص الـ iframes إلا إذا لم نجد فيديو واضحًا في الصفحة نفسها (تجنبًا لفيديوهات الإعلانات)
      if (!found.values.any((c) => c.tier <= 4)) {
        for (final f in frames.take(3)) {
          try {
            _scan(await _get(f, referer: uri.toString()), f, found, hls, <Uri>[], 10);
          } catch (_) {}
        }
      }
    } on SocketException {
      throw TranslateException(_noNet);
    } on http.ClientException {
      throw TranslateException(_noNet);
    } on TimeoutException {
      throw TranslateException(tr('انتهت مهلة فتح الصفحة.', 'Opening the page timed out.'));
    }
    if (found.isEmpty && _isFacebook(uri)) {
      throw TranslateException(tr(
          'ما قدرتش أستخرج فيديو فيسبوك. غالبًا الفيديو خاص أو محتاج تسجيل دخول. افتحه من المتصفح الداخلي وسجّل دخولك واستخدم الأزرار تحت الفيديو.',
          'Could not extract the Facebook video. It is probably private or needs login. Open it in the in-app browser, log in and use the buttons under the video.'));
    }
    if (found.isEmpty) {
      throw TranslateException(hls.isNotEmpty
          ? tr('وجدت الفيديو كبثّ مباشر (m3u8) وهو غير مدعوم حاليًا.', 'The video was found as a live stream (m3u8), which is not supported yet.')
          : tr('لم أجد رابط فيديو مباشر في هذه الصفحة. قد يكون الفيديو يُحمَّل بالجافاسكربت أو يحتاج تسجيل دخول.', 'No direct video link found on this page. The video may be loaded by JavaScript or require login.'));
    }
    final list = found.values.toList()
      ..sort((a, b) => a.tier != b.tier ? a.tier.compareTo(b.tier) : a.order.compareTo(b.order));
    final best = list.first;

    // الجودات المتعددة لنفس الفيديو
    var sib = list.where((c) => c.q != null && c.tier == best.tier && (c.explicit || _norm(c.url) == _norm(best.url))).toList();
    if (sib.length > 8) {
      sib = sib.where((c) => _norm(c.url) == _norm(best.url)).toList();
    }
    final byQ = <int, _Cand>{};
    for (final c in sib) {
      byQ.putIfAbsent(c.q!, () => c);
    }
    if (byQ.length >= 2) {
      final qs = byQ.keys.toList()..sort((a, b) => b.compareTo(a));
      return (page: uri.toString(), title: title, options: [
        for (final q in qs) (label: '${q}p', url: byQ[q]!.url, info: '', key: '', video: null, audio: null)
      ]);
    }

    // لا جودات متعددة: نختار الأكبر حجمًا عند التعادل
    final top = list.where((c) => c.tier == best.tier).take(6).toList();
    var pick = top.first;
    if (top.length > 1) {
      var bestSize = -1;
      for (final c in top) {
        if (_isYoutube(Uri.parse(c.url))) continue;
        final sz = await _size(c.url, uri.toString());
        if (sz > bestSize) {
          bestSize = sz;
          pick = c;
        }
      }
    }
    return (
      page: uri.toString(),
      title: title,
      options: [
        (label: pick.q != null ? '${pick.q}p' : tr('الجودة الأصلية', 'Original quality'), url: pick.url, info: '', key: '', video: null, audio: null)
      ],
    );
  }
}
